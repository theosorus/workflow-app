import SwiftUI

struct RunView: View {
    let studio: Studio

    private var selection: String? { studio.liveAgentID }
    private enum Anchor: Hashable { case latest }

    var body: some View {
        if let run = studio.visibleRun {
            GeometryReader { bounds in
                VStack(spacing: 0) {
                    header(run, compact: bounds.size.width < 840)
                    Divider().overlay(Palette.line)
                    HStack(spacing: 0) {
                        navigation(run).frame(width: min(262, max(212, bounds.size.width * 0.255)))
                        Divider().overlay(Palette.line)
                        content(run)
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

    private func header(_ run: LiveRun, compact: Bool) -> some View {
        HStack(spacing: 16) {
            Image(systemName: run.harness == .fake ? "flask" : "cpu")
                .font(.system(size: 18, weight: .medium)).foregroundStyle(Palette.sky)
                .frame(width: 36, height: 36)
                .background(Palette.sky.opacity(0.11), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 11) {
                    Text(run.harness.title).font(.system(size: 15, weight: .semibold))
                    StatusMark(status: run.status)
                }
                Text(headerDetail(run))
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(Palette.muted)
                    .textSelection(.enabled).help(headerDetail(run))
            }
            Spacer(minLength: 0)
            if !compact, run.reused > 0 {
                RunMetric(name: run.reused == 1 ? "Réutilisé" : "Réutilisés",
                          value: "\(run.reused)", icon: "arrow.counterclockwise", tint: Palette.sky)
            }
            if let duration = run.durationMs {
                RunMetric(name: "Durée", value: runDuration(duration), icon: "timer")
            } else if run.status == "running" {
                TimelineView(.periodic(from: run.startedAt, by: 1)) { time in
                    RunMetric(name: "Durée", value: runDuration(time.date.timeIntervalSince(run.startedAt) * 1_000), icon: "timer")
                }
            }
            VStack(alignment: .trailing, spacing: 5) {
                let value = run.budget.map { "\(run.output.formatted()) / \($0.formatted())" } ?? run.output.formatted()
                RunMetric(name: "Jetons de sortie", value: value)
                if let cap = run.budget, cap > 0 {
                    ProgressView(value: min(1, Double(run.output) / Double(cap)))
                        .tint(run.output >= cap ? Palette.amber : Palette.mint)
                        .frame(width: 136)
                        .accessibilityLabel("Budget de jetons de sortie")
                        .accessibilityValue("\(run.output.formatted()) sur \(cap.formatted())")
                }
            }
        }
        .padding(.horizontal, 17).padding(.vertical, 13)
        .background(Palette.sidebar)
    }

    private func headerDetail(_ run: LiveRun) -> String {
        if run.status == "running" { return run.phase ?? "Démarrage…" }
        let generation = run.generation.flatMap { $0 > 0 ? "Reprise \($0)" : nil }
        return [run.id, generation].compactMap { $0 }.joined(separator: " · ")
    }

    private func navigation(_ run: LiveRun) -> some View {
        let active = run.agents.lazy.filter { $0.status == "running" }.count
        let duplicateLabels = Dictionary(grouping: run.agents, by: \.call.label).filter { $0.value.count > 1 }.keys
        return VStack(alignment: .leading, spacing: 0) {
            Button { studio.liveAgentID = nil } label: {
                HStack(spacing: 8) {
                    Image(systemName: "list.bullet.rectangle")
                    Text("Bilan").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if run.status == "running" { ProgressView().controlSize(.small).accessibilityLabel("En cours") }
                }
                .padding(10)
            }
            .buttonStyle(StudioPlainButton(selected: selection == nil))
            .accessibilityAddTraits(selection == nil ? .isSelected : [])
            .feedbackTarget("run.summary")
            .padding(9)
            HStack(spacing: 7) {
                SectionCaption(text: "Appels")
                Text(run.agents.count.formatted()).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.muted)
                Spacer(minLength: 0)
                if active > 0 {
                    Text("\(active) \(active == 1 ? "actif" : "actifs")")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.sky)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 9)
            Divider().overlay(Palette.line)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        if run.agents.isEmpty {
                            Text(run.status == "running" ? "En attente du premier agent…" : "Aucun appel enregistré.")
                                .font(.system(size: 12)).foregroundStyle(Palette.muted).padding(8)
                        }
                        ForEach(Array(run.agents.enumerated()), id: \.element.id) { index, agent in
                            if let phase = agent.call.phase, index == 0 || run.agents[index - 1].call.phase != phase {
                                Text(phase).font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.muted)
                                    .lineLimit(2).help(phase)
                                    .padding(.horizontal, 8).padding(.top, 7)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            agentButton(agent, repeated: duplicateLabels.contains(agent.call.label)).id(agent.id)
                        }
                    }
                    .padding(.horizontal, 8).padding(.bottom, 12)
                }
                .onChange(of: selection, initial: true) {
                    if let selection { proxy.scrollTo(selection) }
                }
            }
        }
        .background(Palette.sidebar)
    }

    private func agentButton(_ agent: LiveAgent, repeated: Bool) -> some View {
        let selected = selection == agent.id
        return Button { studio.liveAgentID = agent.id } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(agent.call.label).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    StatusMark(status: agent.status)
                    if !agent.gaps.isEmpty {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10)).foregroundStyle(Palette.amber)
                            .accessibilityLabel("Écart de permissions")
                    }
                    Spacer(minLength: 2)
                    if repeated {
                        Text(agent.call.slot).lineLimit(1).truncationMode(.middle)
                            .font(.system(size: 10, design: .monospaced))
                    } else if let duration = agent.durationMs {
                        Text(runDuration(duration)).font(.system(size: 11)).monospacedDigit().lineLimit(1)
                    }
                }
            }
            .padding(9).frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(StudioPlainButton(selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help("\(agent.call.label) · \(agent.call.slot)")
        .feedbackTarget("run.agent.\(agent.id)")
    }

    private func content(_ run: LiveRun) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if let agent = run.agent(selection) {
                        details(agent, run: run) { proxy.scrollTo(Anchor.latest, anchor: .bottom) }
                    } else {
                        summary(run)
                    }
                }
                .padding(18).frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(selection)
        }
    }

    @ViewBuilder private func summary(_ run: LiveRun) -> some View {
        if run.status == "aborted" {
            RunNotice(message: "Exécution arrêtée. Tu peux reprendre depuis l’historique pour retrouver les appels réutilisables.",
                      icon: "stop.circle")
        } else if let error = run.error {
            RunNotice(message: error, icon: "xmark.circle.fill", tint: Palette.rose)
        }
        if !run.warnings.isEmpty {
            ForEach(Array(run.warnings.enumerated()), id: \.offset) { warning in
                RunNotice(message: warning.element)
            }
        }
        let affected = run.agents.filter { !$0.gaps.isEmpty }
        if let first = affected.first {
            let count = affected.reduce(0) { $0 + $1.gaps.count }
            let origin = affected.allSatisfy { $0.status == "cached" } ? " lors de l’appel initial" : ""
            Button { studio.liveAgentID = first.id } label: {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text("\(count) \(count == 1 ? "limite de permissions" : "limites de permissions")\(origin) · Voir \(first.call.label)")
                        .lineLimit(2)
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.amber)
                .padding(12).background(Palette.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
            }
            .buttonStyle(StudioPlainButton()).feedbackTarget("run.permissions")
        }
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
                        Label(studio.runErrorLine.map { "Corriger à la ligne \($0)" } ?? "Voir le script",
                              systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    .buttonStyle(StudioButton(prominent: studio.runErrorLine != nil)).feedbackTarget("run.script")
                }
                if let id = run.journalID {
                    Button { studio.loadHistory(focusing: id) } label: { Label("Voir dans l’historique", systemImage: "clock") }
                        .buttonStyle(StudioButton(prominent: run.recovery == .history)).feedbackTarget("run.history")
                }
            }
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
                Text(studio.stopping ? "Arrêt en cours…" : run.phase ?? "Exécution en cours…")
                    .font(.system(size: 16, weight: .semibold))
            }
            if working.isEmpty {
                Text(run.agents.isEmpty ? "En attente du premier appel." : "En attente de la suite du script.")
                    .foregroundStyle(Palette.muted)
            }
            ForEach(working.prefix(5)) { agent in
                Button { studio.liveAgentID = agent.id } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(agent.call.label).fontWeight(.semibold).foregroundStyle(Palette.ink)
                            Text(agent.activity.last ?? "En attente d’une réponse…")
                                .foregroundStyle(Palette.muted).lineLimit(2)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                    }.padding(10)
                }
                .buttonStyle(StudioPlainButton()).feedbackTarget("run.active.\(agent.id)")
            }
        }
        .font(.system(size: 13)).padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder private func details(_ agent: LiveAgent, run: LiveRun, latest: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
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
        .padding(14).background(Palette.panel, in: RoundedRectangle(cornerRadius: 12))
        if let source = agent.cachedFrom {
            let origin = source.generation == 0 ? "la première exécution" : "la reprise \(source.generation)"
            RunNotice(message: "Réponse réutilisée depuis \(origin). Aucun nouvel appel.", icon: "arrow.counterclockwise", tint: Palette.sky)
        } else if let rerun = agent.rerun {
            RunNotice(message: rerunDescription(rerun),
                      icon: "arrow.clockwise", tint: rerun.effectsUncertain == true ? Palette.amber : Palette.sky)
        }
        if !agent.gaps.isEmpty {
            SectionCaption(text: agent.status == "cached" ? "Permissions de l’appel initial" : "Limites de permissions")
            ForEach(Array(agent.gaps.enumerated()), id: \.offset) { gap in RunNotice(message: gap.element) }
        }
        if let error = agent.error { RunNotice(message: error, icon: "xmark.circle", tint: Palette.rose) }
        if let value = agent.result {
            ResultCard(kind: .agent, subject: agent.call.label, value: value, target: "run.copy-agent",
                       structured: agent.structuredResult)
        } else if agent.status == "ok" || agent.status == "cached" {
            if studio.loadingLiveResults {
                ProgressView("Lecture de la réponse…").controlSize(.small)
            } else if let error = studio.liveResultsError {
                RunNotice(message: error)
                Button("Relire le journal", action: studio.readLiveResultsIfNeeded).buttonStyle(StudioButton())
            } else {
                Text(run.status == "running" ? "La réponse sera disponible à la fin de l’exécution." : "Le journal ne contient aucune valeur pour cet appel.")
                    .foregroundStyle(Palette.muted).font(.system(size: 13))
            }
        }
        if !agent.activity.isEmpty || agent.status == "running" {
            HStack {
                SectionCaption(text: "Activité de l’agent")
                Spacer()
                if agent.activity.count > 3 {
                    Button(action: latest) { Label("Derniers événements", systemImage: "arrow.down") }
                        .buttonStyle(StudioButton())
                }
            }
            if agent.activity.isEmpty {
                Text("En attente du premier événement…").font(.system(size: 13)).foregroundStyle(Palette.muted)
            }
            ForEach(Array(agent.activity.enumerated()), id: \.offset) { item in MonospaceBlock(text: item.element) }
        }
        Text("Appel · \(agent.call.slot)").font(.system(size: 11, design: .monospaced))
            .foregroundStyle(Palette.muted).textSelection(.enabled)
        Color.clear.frame(height: 1).accessibilityHidden(true).id(Anchor.latest)
    }

    private func executionDetails(_ agent: LiveAgent) -> String {
        let call = agent.call
        let executor = Harness(rawValue: call.executor)?.title ?? call.executor
        let requested = call.requestedExecutor.map { "\(Harness(rawValue: $0)?.title ?? $0) demandé" }
        return [call.phase, executor, requested, agent.actualModel ?? call.model].compactMap { $0 }.joined(separator: " · ")
    }

    private func rerunDescription(_ rerun: RunEvent.Rerun) -> String {
        let reason = switch rerun.reason {
        case "changed": "La configuration de cet appel a changé."
        case "input-changed": "Les données de l’étape précédente ont changé."
        case "new": "Cet appel est nouveau."
        case "after-writer", "overlap": "Un autre agent a pu modifier les fichiers utilisés par cet appel."
        case "unfinished": "L’appel précédent n’était pas terminé."
        case "failed": "L’appel précédent n’a pas abouti."
        case "removed": "L’appel était absent de la dernière exécution."
        default: "Le journal ne permettait pas de réutiliser le résultat."
        }
        return "Nouvel appel. " + reason + (rerun.effectsUncertain == true ? " Vérifie les effets du précédent appel." : "")
    }
}
