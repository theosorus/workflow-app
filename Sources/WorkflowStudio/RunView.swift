import SwiftUI

/// The Exécution tab: where the run stands, then the launched graph or the board of agents.
struct RunView: View {
    let studio: Studio

    private var selection: String? { studio.liveAgentID }

    var body: some View {
        if let run = studio.visibleRun {
            GeometryReader { bounds in
                VStack(spacing: 0) {
                    header(run)
                    RunOverview(run: run, upcoming: studio.upcomingNodes.count)
                        .padding(.horizontal, 12).padding(.bottom, 10)
                    Divider().overlay(Palette.line)
                    switch studio.runLayout {
                    case .graph: RunGraphView(studio: studio, run: run)
                    case .board: board(run, width: bounds.size.width)
                    }
                }
                .id(run.executionID)
            }
        } else {
            VStack(spacing: 0) {
                EmptyPanel(icon: "waveform", title: "Aucune exécution en cours",
                           message: "Lance ce workflow pour suivre ses agents en direct. Les résultats précédents sont dans l’historique.")
                Button { studio.loadHistory() } label: { Label("Ouvrir l’historique", systemImage: "clock") }
                    .buttonStyle(StudioButton())
                    .feedbackTarget("run.history")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func header(_ run: LiveRun) -> some View {
        let harnesses = run.harnesses
        return HStack(spacing: 12) {
            if harnesses.count > 1 { HarnessStack(harnesses: harnesses, size: 24) }
            else { HarnessLogo(harness: harnesses.first ?? run.harness, size: 18) }
            StatusMark(status: run.status)
            Text(headerDetail(run))
                .font(.system(size: 12)).lineLimit(1).truncationMode(.middle).foregroundStyle(Palette.muted)
                .textSelection(.enabled).help([run.harness.title, run.id].compactMap { $0 }.joined(separator: " · "))
            Spacer(minLength: 0)
            if run.harness == .fake { Text("Simulation").font(.system(size: 12)).foregroundStyle(Palette.muted).fixedSize() }
            HStack(spacing: 2) {
                ForEach(Studio.RunLayout.allCases, id: \.self) { layout in
                    Button { show(layout, run: run) } label: {
                        Label(layout.title, systemImage: layout.icon)
                            .font(.system(size: 12, weight: .medium)).padding(.horizontal, 9).frame(height: 26)
                    }
                    .studioTab(selected: studio.runLayout == layout)
                    .feedbackTarget("run.layout.\(layout.rawValue)")
                }
            }
        }
        .padding(.horizontal, 15).frame(height: 44)
    }

    /// The agent being read stays open from one layout to the other.
    private func show(_ layout: Studio.RunLayout, run: LiveRun) {
        if layout == .graph, let node = run.agent(selection)?.call.node { studio.runNodeID = node }
        studio.runLayout = layout
    }

    private func headerDetail(_ run: LiveRun) -> String {
        if run.status == "running" { return run.phase ?? AppLocalization.text("Démarrage…") }
        let count = run.agents.count
        let agents = AppLocalization.plural("run.agentCount", count: count)
        let generation = run.generation.flatMap { $0 > 0 ? AppLocalization.text("run.resumeGeneration", params: ["generation": AppLocalization.number($0)]) : nil }
        return [agents, generation].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder private func board(_ run: LiveRun, width: CGFloat) -> some View {
        if run.status == "running", selection == nil, !run.agents.isEmpty {
            // While agents work, the question is who is doing what.
            RunBoard(studio: studio, run: run)
        } else {
            HStack(spacing: 0) {
                navigation(run).frame(width: min(290, max(228, width * 0.27)))
                Rectangle().fill(Palette.line).frame(width: 1)
                content(run)
            }
        }
    }

    private func navigation(_ run: LiveRun) -> some View {
        let duplicateLabels = Dictionary(grouping: run.agents, by: \.call.label).filter { $0.value.count > 1 }.keys
        return VStack(alignment: .leading, spacing: 0) {
            Button { studio.liveAgentID = nil } label: {
                HStack(spacing: 8) {
                    Image(systemName: run.status == "running" ? "rectangle.split.3x1" : "list.bullet.rectangle")
                        .font(.system(size: 12.5)).frame(width: 18)
                    Text(AppLocalization.text(run.status == "running" ? "Tableau des agents" : "Bilan")).font(.system(size: 13, weight: .medium))
                    Spacer(minLength: 0)
                    Text("\(run.agents.count)").font(.system(size: 12)).monospacedDigit().foregroundStyle(Palette.muted)
                }
                .padding(.horizontal, 9).frame(height: 32)
            }
            .buttonStyle(StudioPlainButton(selected: selection == nil))
            .accessibilityAddTraits(selection == nil ? .isSelected : [])
            .feedbackTarget("run.summary")
            .padding(8)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if run.agents.isEmpty {
                            Text(AppLocalization.text(run.status == "running" ? "En attente du premier agent…" : "Aucun appel enregistré."))
                                .font(.system(size: 12)).foregroundStyle(Palette.muted).padding(8)
                        }
                        ForEach(Array(run.agents.enumerated()), id: \.element.id) { index, agent in
                            if let phase = agent.call.phase, index == 0 || run.agents[index - 1].call.phase != phase {
                                Text(phase).font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.muted)
                                    .lineLimit(2).help(phase)
                                    .padding(.horizontal, 4).padding(.top, index == 0 ? 0 : 8)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            CallCard(agent: agent, slot: duplicateLabels.contains(agent.call.label) ? agent.call.slot : nil,
                                     selected: selection == agent.id) { studio.liveAgentID = agent.id }
                                .id(agent.id)
                        }
                    }
                    .padding(.horizontal, 10).padding(.bottom, 12)
                }
                .onChange(of: selection, initial: true) {
                    if let selection { proxy.scrollTo(selection) }
                }
            }
        }
    }

    @ViewBuilder private func content(_ run: LiveRun) -> some View {
        if let agent = run.agent(selection) {
            AgentRunDetails(studio: studio, run: run, agent: agent,
                            back: AppLocalization.text(run.status == "running" ? "Tableau des agents" : "Bilan"))
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) { RunSummary(studio: studio, run: run) }
                    .padding(18).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// The outcome of a run: errors, changed files, the result and the way forward.
struct RunSummary: View {
    let studio: Studio
    let run: LiveRun

    var body: some View {
        if run.status == "aborted" {
            RunNotice(message: "Exécution arrêtée. Tu peux reprendre depuis l’historique pour retrouver les appels réutilisables.",
                      icon: "stop.circle")
        } else if let error = run.displayError {
            RunNotice(message: error, icon: "exclamationmark.circle", tint: run.status == "partial" ? Palette.amber : Palette.rose)
            FailedAgents(studio: studio, run: run)
        }
        if !run.displayWarnings.isEmpty {
            ForEach(Array(run.displayWarnings.enumerated()), id: \.offset) { warning in
                RunNotice(message: warning.element)
            }
        }
        ChangedFiles(studio: studio, agents: run.agents)
        if let result = run.result {
            ResultCard(kind: .workflow, subject: run.workflow, value: result,
                       target: "run.copy-result", structured: run.structuredResult)
            if run.harness == .fake && !run.agents.isEmpty {
                Text("En simulation, « fake » indique une réponse d’exemple. Aucun modèle réel n’a été appelé.")
                    .font(.system(size: 12)).foregroundStyle(Palette.muted).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else if run.status == "running" {
            progress(run)
        } else if run.error == nil && run.status != "aborted" {
            Text("Le script s’est terminé sans renvoyer de valeur.").font(.system(size: 13)).foregroundStyle(Palette.muted)
        }
        if run.status != "running" {
            HStack {
                if run.status == "completed", run.harness == .fake, (studio.selectedFile?.launch?.harness ?? .fake) == .fake, !studio.running {
                    Button(action: studio.showWorkflowSettings) { Label("Choisir un modèle", systemImage: "cpu") }
                        .buttonStyle(StudioButton()).feedbackTarget("run.choose-model")
                }
                if run.recovery == .runtime {
                    RuntimeSetupButton(studio: studio, target: "run.runtime")
                } else if run.recovery == .settings {
                    Button("Vérifier le lancement", action: studio.prepareLaunch)
                        .buttonStyle(StudioButton(prominent: true)).feedbackTarget("run.settings")
                } else if run.recovery == nil && (run.status == "failed" || run.status == "partial") {
                    Button {
                        if let line = studio.runErrorLine { studio.revealAgentSource(line: line) }
                        else { studio.showTab(.code) }
                    } label: {
                        Label(studio.runErrorLine.map {
                            AppLocalization.text("run.fixAtLine", params: ["line": AppLocalization.number($0)])
                        } ?? AppLocalization.text("Voir le script"), systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    .buttonStyle(StudioButton(prominent: studio.runErrorLine != nil)).feedbackTarget("run.script")
                }
                if let id = run.journalID {
                    Button { studio.loadHistory(focusing: id) } label: { Label("Voir dans l’historique", systemImage: "clock") }
                        .buttonStyle(StudioButton(prominent: run.recovery == .history)).feedbackTarget("run.history")
                }
            }
        }
        let affected = run.agents.filter { !$0.gaps.isEmpty }
        if let first = affected.first {
            let count = affected.reduce(0) { $0 + $1.gaps.count }
            let origin = affected.allSatisfy { $0.status == "cached" } ? AppLocalization.text("run.initialCallSuffix") : ""
            Button { studio.liveAgentID = first.id } label: {
                HStack {
                    Image(systemName: "lock")
                    Text(AppLocalization.plural("run.permissionSummary", count: count, params: [
                        "agent": first.call.label,
                        "origin": origin,
                    ]))
                        .lineLimit(2)
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .font(.system(size: 12)).padding(.horizontal, 12).frame(minHeight: 36)
            }
            .buttonStyle(StudioPlainButton()).feedbackTarget("run.permissions")
        }
        if !run.logs.isEmpty {
            SectionCaption(text: "Journal du script")
            MonospaceBlock(text: run.logs.joined(separator: "\n"))
        }
        if !run.diagnostics.isEmpty {
            DisclosureGroup("Diagnostics du runtime") {
                MonospaceBlock(text: run.diagnostics).padding(.top, 7)
            }
            .font(.system(size: 12, weight: .medium))
        }
    }

    @ViewBuilder private func progress(_ run: LiveRun) -> some View {
        let working = run.agents.filter { $0.status == "running" }
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                ProgressView().controlSize(.small)
                Text(studio.stopping ? AppLocalization.text("Arrêt en cours…") : run.phase ?? AppLocalization.text("Exécution en cours…"))
                    .font(.system(size: 16, weight: .semibold))
            }
            if working.isEmpty {
                Text(AppLocalization.text(run.agents.isEmpty ? "En attente du premier appel." : "En attente de la suite du script."))
                    .foregroundStyle(Palette.muted)
            }
            ForEach(working.prefix(5)) { agent in
                Button { studio.liveAgentID = agent.id } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(agent.call.label).fontWeight(.semibold).foregroundStyle(Palette.ink)
                            Text(agent.steps.last?.headline ?? AppLocalization.text("En attente d’une réponse…"))
                                .foregroundStyle(Palette.muted).lineLimit(2)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                    }.padding(10)
                }
                .buttonStyle(StudioPlainButton()).feedbackTarget("run.active.\(agent.id)")
            }
        }
        .font(.system(size: 13))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What one agent did, live. The board and the graph of the Exécution tab both open it.
struct AgentRunDetails: View {
    let studio: Studio
    let run: LiveRun
    let agent: LiveAgent
    /// Where the back button leads.
    let back: String
    private enum Anchor: Hashable { case latest }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: studio.leaveAgent) {
                    Label(back, systemImage: "chevron.left")
                        .font(.system(size: 12.5, weight: .medium)).padding(.horizontal, 8).frame(height: 28)
                }
                .buttonStyle(StudioPlainButton())
                .keyboardShortcut(.escape, modifiers: [])
                .help(AppLocalization.text("Revenir en arrière  Échap"))
                .feedbackTarget("run.back")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).frame(height: 40)
            Divider().overlay(Palette.line)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        details { proxy.scrollTo(Anchor.latest, anchor: .bottom) }
                    }
                    .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .id(agent.id)
    }

    @ViewBuilder private func details(latest: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center) {
                HarnessLogo(harness: agent.call.harness ?? .fake, size: 22)
                Text(agent.call.label).font(.system(size: 17, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 10)
                StatusMark(status: agent.status).fixedSize()
            }
            Text(executionDetails(agent))
                .font(.system(size: 12)).foregroundStyle(Palette.muted).textSelection(.enabled)
            HStack(spacing: 14) {
                if let duration = agent.durationMs { RunMetric(name: "Durée", value: runDuration(duration)) }
                RunMetric(name: "Entrée", value: agent.input.formatted())
                RunMetric(name: "Sortie", value: agent.output.formatted())
                if let attempts = agent.attempts, attempts > 1 { RunMetric(name: "Essais", value: "\(attempts)") }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if let source = agent.cachedFrom {
            let origin = source.generation == 0 ? AppLocalization.text("run.firstExecution")
                : AppLocalization.text("run.resumeGeneration", params: ["generation": AppLocalization.number(source.generation)])
            RunNotice(message: AppLocalization.text("run.reusedFrom", params: ["origin": origin]), icon: "arrow.counterclockwise", tint: Palette.sky)
        } else if let rerun = agent.rerun {
            RunNotice(message: rerunDescription(rerun),
                      icon: "arrow.clockwise", tint: rerun.effectsUncertain == true ? Palette.amber : Palette.sky)
        }
        if let error = agent.displayError {
            RunNotice(message: error, icon: "exclamationmark.circle", tint: Palette.rose)
            HStack(spacing: 8) {
                if agent.connectionProblem, run.harness.isReal, let harness = agent.call.harness { LoginButton(studio: studio, harness: harness) }
                if run.status != "running" { RetryMenu(studio: studio, title: AppLocalization.text("Relancer cet agent"), agents: [agent]) }
            }
            if let detail = agent.displayErrorDetail {
                DisclosureGroup(AppLocalization.text("Message d’origine")) { MonospaceBlock(text: detail).padding(.top, 6) }
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
            }
        }
        ChangedFiles(studio: studio, agents: [agent])
        if let value = agent.result {
            ResultCard(kind: .agent, subject: agent.call.label, value: value, target: "run.copy-agent",
                       structured: agent.structuredResult)
        } else if agent.status == "ok" || agent.status == "cached" {
            if studio.loadingLiveResults {
                ProgressView(AppLocalization.text("Lecture de la réponse…")).controlSize(.small)
            } else if let issue = studio.liveResultsError {
                RunNotice(message: issue.displayMessage)
                Button("Relire le journal", action: studio.readLiveResultsIfNeeded).buttonStyle(StudioButton())
            } else {
                Text(AppLocalization.text(run.status == "running" ? "La réponse sera disponible à la fin de l’exécution." : "Le journal ne contient aucune valeur pour cet appel."))
                    .foregroundStyle(Palette.muted).font(.system(size: 13))
            }
        }
        if !agent.steps.isEmpty || agent.status == "running" {
            HStack {
                SectionCaption(text: agent.status == "running" ? "En direct" : AppLocalization.plural("agent.timelineCount", count: agent.steps.count))
                Spacer()
                if agent.steps.count > 8 {
                    Button(action: latest) { Label("Dernière étape", systemImage: "arrow.down") }
                        .buttonStyle(StudioButton())
                }
            }
            AgentTimeline(steps: agent.steps, running: agent.status == "running")
        }
        if !agent.displayGaps.isEmpty {
            SectionCaption(text: agent.status == "cached" ? "Permissions de l’appel initial" : "Limites de permissions")
            ForEach(Array(agent.displayGaps.enumerated()), id: \.offset) { gap in RunNotice(message: gap.element, icon: "lock", tint: Palette.muted) }
        }
        Text(AppLocalization.text("Appel · {slot}", params: ["slot": agent.call.slot])).font(.system(size: 11, design: .monospaced))
            .foregroundStyle(Palette.muted).textSelection(.enabled)
        Color.clear.frame(height: 1).accessibilityHidden(true).id(Anchor.latest)
    }

    private func executionDetails(_ agent: LiveAgent) -> String {
        let call = agent.call
        let executor = Harness(rawValue: call.executor)?.title ?? call.executor
        let requested = call.requestedExecutor.map {
            AppLocalization.text("run.requestedHarness", params: ["harness": Harness(rawValue: $0)?.title ?? $0])
        }
        return [call.phase, executor, requested, agent.actualModel ?? call.model].compactMap { $0 }.joined(separator: " · ")
    }

    private func rerunDescription(_ rerun: RunEvent.Rerun) -> String {
        let key = switch rerun.reason {
        case "changed": "run.rerun.changed"
        case "input-changed": "run.rerun.input-changed"
        case "new": "run.rerun.new"
        case "after-writer", "overlap": "run.rerun.overlap"
        case "unfinished": "run.rerun.unfinished"
        case "failed": "run.rerun.failed"
        case "removed": "run.rerun.removed"
        default: "run.rerun.default"
        }
        return AppLocalization.text("run.rerunNewCall") + " " + AppLocalization.text(key)
            + (rerun.effectsUncertain == true ? AppLocalization.text("run.rerunEffects") : "")
    }
}

/// The causes once, with the way out, instead of one banner per agent.
private struct FailedAgents: View {
    let studio: Studio
    let run: LiveRun

    var body: some View {
        let failed = run.agents.filter { $0.error != nil }
        let causes = Dictionary(grouping: failed, by: { $0.displayError ?? "" }).sorted { $0.value.count > $1.value.count }
        ForEach(causes, id: \.key) { cause, agents in
            VStack(alignment: .leading, spacing: 11) {
                ForEach(agents.prefix(5)) { agent in
                    Button { studio.liveAgentID = agent.id } label: {
                        HStack(spacing: 9) {
                            HarnessLogo(harness: agent.call.harness ?? .fake, size: 16)
                            Text(agent.call.label).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.muted)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).feedbackTarget("run.failed.\(agent.id)")
                }
                if agents.count > 5 { Text(AppLocalization.plural("retry.moreAgents", count: agents.count - 5)).font(.system(size: 12)).foregroundStyle(Palette.muted) }
                Text(cause).font(.system(size: 13)).foregroundStyle(Palette.rose).lineSpacing(2).lineLimit(8)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if run.harness.isReal, agents[0].connectionProblem, let harness = agents[0].call.harness { LoginButton(studio: studio, harness: harness) }
                    RetryMenu(studio: studio, title: agents.count > 1
                        ? AppLocalization.plural("retry.agents", count: agents.count)
                        : AppLocalization.text("Relancer cet agent"), agents: agents)
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .studioCard(tone: Palette.rose)
        }
    }
}

/// What the agents wrote, and where. Reported by their tools: a shell command
/// can change other files, so this never claims to be the whole diff.
private struct ChangedFiles: View {
    let studio: Studio
    let agents: [LiveAgent]
    @State private var expanded = false

    private struct Copy: Identifiable {
        let id: String
        let label: String
    }

    var body: some View {
        let copies = agents.compactMap { agent in agent.worktree.map { Copy(id: $0, label: agent.call.label) } }
        let root = directory
        let files = agents.filter { !$0.isolated }.flatMap(\.editedFiles)
            .map { $0.hasPrefix("/") || root.isEmpty ? $0 : root + "/" + $0 }
            .reduce(into: [String]()) { list, path in if !list.contains(path) { list.append(path) } }
        if !files.isEmpty || !copies.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if !files.isEmpty {
                    SectionCaption(text: AppLocalization.plural("run.modifiedFiles", count: files.count))
                    ForEach(expanded ? files : Array(files.prefix(8)), id: \.self) { path in row(path, icon: "doc.text", title: shortened(path)) }
                    if files.count > 8, !expanded {
                        Button(AppLocalization.plural("run.showFiles", count: files.count)) { expanded = true }.buttonStyle(StudioButton())
                    }
                }
                if !copies.isEmpty {
                    SectionCaption(text: AppLocalization.plural("run.isolatedCopies", count: copies.count))
                    ForEach(copies) { copy in row(copy.id, icon: "arrow.triangle.branch", title: copy.label) }
                    Text("Ces changements ne sont pas dans ton dossier de travail. Relis chaque copie, puis reprends ce que tu veux garder.")
                        .font(.system(size: 12)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .feedbackTarget("run.files")
        }
    }

    private var directory: String {
        studio.visibleRun?.id.flatMap { studio.library.previousRuns?[$0]?.options.workingDirectory } ?? ""
    }

    private func shortened(_ path: String) -> String {
        let root = directory
        for prefix in [root, "/private" + root] where !root.isEmpty && path.hasPrefix(prefix + "/") { return String(path.dropFirst(prefix.count + 1)) }
        return NSString(string: path).abbreviatingWithTildeInPath
    }

    private func row(_ path: String, icon: String, title: String) -> some View {
        let exists = path.hasPrefix("/") && FileManager.default.fileExists(atPath: path)
        return Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) } label: {
            HStack(spacing: 9) {
                Image(systemName: icon).font(.system(size: 12)).foregroundStyle(Palette.muted).frame(width: 18)
                Text(title).font(.system(size: 12.5, design: icon == "doc.text" ? .monospaced : .default)).foregroundStyle(Palette.ink)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if exists { Image(systemName: "arrow.up.right").font(.system(size: 10)).foregroundStyle(Palette.muted) }
            }
            .padding(.horizontal, 6).frame(minHeight: 26)
        }
        .buttonStyle(StudioPlainButton()).disabled(!exists)
        .help(exists ? AppLocalization.text("studio.finderHelp", params: ["path": path]) : path)
        .contextMenu {
            Button("Copier le chemin") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(path, forType: .string) }
        }
    }
}

private struct LoginButton: View {
    let studio: Studio
    let harness: Harness

    var body: some View {
        Button {
            do { try harness.openLogin() } catch { studio.present(error) }
        } label: { Label(AppLocalization.text("Se reconnecter à {harness}", params: ["harness": harness.title]), systemImage: "terminal") }
            .buttonStyle(StudioButton()).fixedSize()
            .help(AppLocalization.text("harness.openLoginHelp", params: ["harness": harness.title]))
            .feedbackTarget("run.login.\(harness.rawValue)")
    }
}

/// Resume the run: finished agents keep their answer, these ones start again.
private struct RetryMenu: View {
    let studio: Studio
    let title: String
    let agents: [LiveAgent]

    var body: some View {
        if studio.canRetry(agents) {
            let current = Set(agents.compactMap(\.call.harness))
            HStack(spacing: 8) {
                Button { studio.retry(agents, with: nil) } label: { Label(title, systemImage: "arrow.clockwise") }
                    .buttonStyle(StudioButton(prominent: true)).fixedSize()
                    .localizedHelp("Reprendre cette exécution. Tu choisis dans la feuille ce qui est réutilisé.")
                    .feedbackTarget("run.retry")
                if let model = studio.workflowModel(for: agents) {
                    Button { studio.retryWithWorkflowModel(agents) } label: {
                        Label(AppLocalization.text("avec {model}", params: ["model": model]), systemImage: "cpu").lineLimit(1).truncationMode(.middle)
                    }
                    .buttonStyle(StudioButton()).fixedSize()
                    .help(AppLocalization.plural("retry.removeModel", count: agents.count, params: ["model": model]))
                    .feedbackTarget("run.retry.model")
                }
                if studio.canReroute(agents) {
                    ForEach(HarnessProfiles.supported.filter { !current.contains($0) && studio.runtime.executable(for: $0) != nil }) { harness in
                        Button { studio.retry(agents, with: harness) } label: {
                            HStack(spacing: 6) { Text(AppLocalization.text("avec")); HarnessLogo(harness: harness, size: 15) }
                        }
                        .buttonStyle(StudioButton()).fixedSize()
                        .help(AppLocalization.plural("retry.assignHarness", count: agents.count, params: ["harness": harness.title]))
                        .accessibilityLabel(AppLocalization.text("Relancer avec {harness}", params: ["harness": harness.title]))
                        .feedbackTarget("run.retry.\(harness.rawValue)")
                    }
                }
            }
        }
    }
}

extension LiveRun {
    /// What the agents were asked to run on, in a stable order.
    var harnesses: [Harness] {
        let used = Set(agents.compactMap(\.call.harness).filter(\.isReal))
        return HarnessProfiles.supported.filter(used.contains)
    }
}

/// One agent call: the same card in the board, in the list and in the history.
struct CallCard: View {
    let agent: LiveAgent
    var slot: String?
    var selected = false
    var target = "run.agent"
    let action: () -> Void
    @State private var hovered = false

    private var failed: Bool { ["error", "unfinished"].contains(agent.status) }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 10) {
                    HarnessLogo(harness: agent.call.harness ?? .fake, size: 18).padding(.top, 1)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(agent.call.label).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                            .lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Text([agent.call.harness?.title, agent.shortModel, slot].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 11.5)).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12).padding(.top, 11).padding(.bottom, 10)
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
                HStack(spacing: 6) {
                    if agent.status == "running" {
                        WorkSpinner(size: 11)
                        Text(agent.headline ?? AppLocalization.text("Démarre")).truncationMode(.middle)
                            .foregroundStyle(agent.blocked == nil ? Palette.sky : Palette.amber).help(agent.blocked ?? "")
                    } else {
                        let mark = StatusMark(status: agent.status)
                        Text(mark.text).foregroundStyle(mark.color)
                    }
                    Spacer(minLength: 4)
                    if agent.status == "running", let start = agent.startedAt {
                        ElapsedTime(since: start).foregroundStyle(Palette.muted)
                    } else if let duration = agent.durationMs {
                        Text(runDuration(duration)).monospacedDigit().foregroundStyle(Palette.muted).fixedSize()
                    }
                }
                .font(.system(size: 11.5)).lineLimit(1).padding(.horizontal, 12).frame(height: 30)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioCard(tone: failed ? Palette.rose : nil, brand: agent.call.harness?.tint, selected: selected, hovered: hovered)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help("\(agent.call.label) · \(agent.call.slot)")
        .feedbackTarget("\(target).\(agent.id)")
    }
}

/// Live view of a run: what comes next, what works, what needs a look, what is done.
private struct RunBoard: View {
    let studio: Studio
    let run: LiveRun

    private var upcoming: [GraphNode] { studio.upcomingNodes }

    var body: some View {
        let working = run.agents.filter { $0.status == "running" }
        let failed = run.agents.filter { ["error", "unfinished"].contains($0.status) }
        let done = run.agents.filter { !["running", "error", "unfinished"].contains($0.status) }
        let next = upcoming
        let blocked = working.first { $0.blocked != nil }
        return VStack(spacing: 0) {
            if let blocked, let reason = blocked.blocked {
                RunNotice(message: AppLocalization.text("run.waitingForProvider", params: [
                    "agent": blocked.call.label,
                    "harness": blocked.call.harness?.title ?? AppLocalization.text("run.itsProvider"),
                    "reason": reason,
                ]), icon: "hourglass")
                    .padding(10)
                Divider().overlay(Palette.line)
            }
            columns(working: working, failed: failed, done: done, next: next)
        }
    }

    private func columns(working: [LiveAgent], failed: [LiveAgent], done: [LiveAgent], next: [GraphNode]) -> some View {
        HStack(spacing: 0) {
            column("À venir", Palette.muted, count: next.count) {
                ForEach(next) { node in
                    let harness = node.visibleHarness(inheriting: run.harness, source: studio.graph?.source)
                    HStack(alignment: .top, spacing: 10) {
                        HarnessLogo(harness: harness ?? .fake, size: 16).opacity(0.7)
                        Text(node.displayTitle).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Palette.muted)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(11)
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.09), style: StrokeStyle(dash: [4, 4])) }
                }
            }
            separator
            column("En cours", Palette.sky, count: working.count) { cards(working) }
            separator
            column("À vérifier", Palette.rose, count: failed.count) { cards(failed) }
            separator
            column("Terminés", Palette.mint, count: done.count) { cards(done.reversed()) }
        }
    }

    private var separator: some View { Rectangle().fill(Palette.line).frame(width: 1) }

    private func cards(_ agents: [LiveAgent]) -> some View {
        ForEach(agents) { agent in CallCard(agent: agent) { studio.liveAgentID = agent.id } }
    }

    private func column<Content: View>(_ title: String, _ tint: Color, count: Int, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Circle().fill(tint).frame(width: 7, height: 7).accessibilityHidden(true)
                Text(AppLocalization.viewText(title)).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer(minLength: 0)
                Text("\(count)").font(.system(size: 12)).monospacedDigit().foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 14).frame(height: 40)
            Divider().overlay(Palette.line)
            ScrollView { LazyVStack(spacing: 10, content: content).padding(11) }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Tool calls read as short actions. Their output stays one click away.
struct AgentTimeline: View {
    let steps: [AgentStep]
    let running: Bool
    @State private var opened: Set<Int> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(steps) { step in
                switch step.kind {
                case .text:
                    AgentProse(text: step.displayTitle).padding(.vertical, 6).padding(.leading, 28)
                case .notice:
                    Label(step.displayTitle, systemImage: step.icon).font(.system(size: 12)).foregroundStyle(Palette.muted)
                        .padding(.vertical, 4).padding(.leading, 4)
                case .waiting:
                    RunNotice(message: "\(step.displayTitle). \(step.displayOutput ?? "")", icon: step.icon).padding(.vertical, 4)
                case .tool: tool(step)
                }
            }
            if running {
                HStack(spacing: 10) {
                    WorkSpinner().frame(width: 18)
                    Text(AppLocalization.text(steps.isEmpty ? "L’agent démarre…" : "Au travail…")).font(.system(size: 12.5)).foregroundStyle(Palette.sky)
                }
                .padding(.vertical, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tool(_ step: AgentStep) -> some View {
        let open = opened.contains(step.id)
        let expandable = step.displayOutput?.isEmpty == false
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                if open { opened.remove(step.id) } else { opened.insert(step.id) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: step.ok == false ? "exclamationmark.circle" : step.icon).font(.system(size: 12))
                        .foregroundStyle(step.ok == false ? Palette.rose : Palette.muted).frame(width: 18)
                    Text(step.displayTitle).foregroundStyle(Palette.muted)
                    if let target = step.target {
                        Text(target).font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.ink)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    if expandable {
                        Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Palette.muted)
                    }
                }
                .font(.system(size: 12.5)).padding(.horizontal, 4).frame(minHeight: 26)
            }
            .buttonStyle(StudioPlainButton()).disabled(!expandable)
            .accessibilityLabel(step.headline).accessibilityValue(step.ok == false ? AppLocalization.text("Échec") : "")
            if open, let output = step.displayOutput { MonospaceBlock(text: String(output.prefix(8_000))).padding(.leading, 28) }
        }
    }
}

struct AgentProse: View {
    let text: String

    var body: some View {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        Text((try? AttributedString(markdown: text, options: options)) ?? AttributedString(text))
            .font(.system(size: 13)).lineSpacing(3).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
