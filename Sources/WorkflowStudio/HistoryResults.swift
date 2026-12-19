import SwiftUI

struct HistoryResults: View {
    let studio: Studio
    let run: HistoryRun
    let snapshot: RunInspection
    @State private var expandedCalls: Set<String> = []
    @State private var lastExpanded: String?
    @State private var showingCalls = false
    @State private var callQuery = ""

    private var receipt: RunReceipt? { studio.historyBrowser.receipt }
    private var latest: RunInspection.Generation? { snapshot.generations.last }

    // Keep small runs on one page. A long result must not bury the list of agents.
    private var sections: Bool {
        guard !snapshot.replayEntries.isEmpty else { return false }
        if snapshot.replayEntries.count > 8 { return true }
        guard let result = receipt?.result else { return false }
        return result.utf8.count > 700 || result.split(separator: "\n", maxSplits: 8).count > 8
    }

    var body: some View {
        VStack(spacing: 0) {
            if sections {
                HStack(spacing: 6) {
                    sectionButton("Bilan", calls: false)
                    sectionButton(AppLocalization.text("history.callsWithCount", params: ["count": AppLocalization.number(snapshot.replayEntries.count)]), calls: true)
                    Spacer(minLength: 8)
                    if showingCalls && snapshot.replayEntries.count > 1 {
                        SearchField(text: $callQuery, placeholder: "Rechercher un appel")
                            .frame(maxWidth: 245)
                            .feedbackTarget("history.calls.search")
                    }
                }
                .padding(.horizontal, 16).frame(height: 52)
                Divider().overlay(Palette.line)
            }
            ScrollViewReader { proxy in
                results.id(showingCalls ? callQuery : nil)
                    .onChange(of: lastExpanded) {
                        if let id = lastExpanded { proxy.scrollTo(id) }
                    }
            }
        }
    }

    private func sectionButton(_ title: String, calls: Bool) -> some View {
        let selected = showingCalls == calls
        return Button { showingCalls = calls } label: {
            Text(AppLocalization.viewText(title)).font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 13).frame(height: 32)
        }
        .buttonStyle(StudioPlainButton(selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .feedbackTarget(calls ? "history.calls" : "history.overview")
    }

    private var calls: some View {
        let query = callQuery.trimmed
        let rows = query.isEmpty ? snapshot.replayEntries : snapshot.replayEntries.filter { entry in
            entry.label.localizedStandardContains(query) || entry.slot.localizedStandardContains(query)
                || (Harness(rawValue: entry.executor)?.title ?? entry.executor).localizedStandardContains(query)
        }
        return Group {
            HStack {
                SectionCaption(text: "Appels du journal")
                Text(AppLocalization.number(rows.count)).font(.system(size: 11)).foregroundStyle(Palette.muted)
                Spacer()
            }
            if rows.isEmpty {
                Text(AppLocalization.text(query.isEmpty ? "Aucun appel d’agent enregistré." : "Aucun appel ne correspond à cette recherche."))
                    .font(.system(size: 13)).foregroundStyle(Palette.muted)
                    .feedbackTarget("history.calls.empty")
            } else {
                ForEach(rows) { entry in call(entry).id(entry.id) }
            }
        }
    }

    private var results: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 15) {
                if !showingCalls {
                    overview
                    warnings
                    if let result = receipt?.result {
                        ResultCard(kind: .workflow, subject: run.workflow ?? run.id,
                                   value: result, target: "history.copy-result",
                                   structured: receipt?.structuredResult == true)
                    } else if studio.displayedStatus(for: run) == "completed" {
                        Text(AppLocalization.text(receipt == nil ? "Aucun bilan local pour cette exécution. Les réponses disponibles figurent dans le journal."
                                             : "Le script s’est terminé sans renvoyer de valeur."))
                            .font(.system(size: 12)).foregroundStyle(Palette.muted).lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !sections || showingCalls { calls }
                if !showingCalls {
                    if snapshot.generations.count > 1 {
                        DisclosureGroup("Exécution initiale et reprises") {
                            VStack(spacing: 10) {
                                ForEach(snapshot.generations.reversed(), id: \.generation) { item in
                                    HStack {
                                        Text(generationName(item.generation)).fontWeight(.semibold)
                                        Text(AppLocalization.plural("history.startedCalls", count: item.started) + " · "
                                             + AppLocalization.plural("history.reusedCalls", count: item.reused))
                                            .foregroundStyle(Palette.muted)
                                        Spacer()
                                        StatusMark(status: item.unconfirmed == true ? "unconfirmed" : item.status ?? "incomplete")
                                    }
                                }
                            }.padding(.top, 11)
                                .feedbackTarget("history.generations.details")
                        }
                        .font(.system(size: 12)).padding(12)
                        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 10))
                        .feedbackTarget("history.generations")
                    }
                    reference
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(18)
        }
    }

    private var overview: some View {
        let started = latest?.started ?? run.started ?? 0
        let reused = latest?.reused ?? run.reused ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 17) {
                RunMetric(name: started == 1 ? "Appel lancé" : "Appels lancés", value: AppLocalization.number(started), icon: "play", tint: Palette.sky)
                if reused > 0 {
                    RunMetric(name: reused == 1 ? "Réutilisé" : "Réutilisés", value: AppLocalization.number(reused),
                              icon: "arrow.counterclockwise", tint: Palette.sky)
                }
                if let time = receipt?.durationMs {
                    RunMetric(name: "Durée", value: runDuration(time), icon: "timer")
                }
            }
            if let receipt, receipt.input > 0 || receipt.output > 0 {
                HStack(spacing: 17) {
                    RunMetric(name: "Jetons d’entrée", value: AppLocalization.number(receipt.input))
                    RunMetric(name: "Jetons de sortie", value: AppLocalization.number(receipt.output))
                }
            }
        }
    }

    @ViewBuilder private var warnings: some View {
        if studio.displayedStatus(for: run) == "running" {
            RunNotice(message: "Exécution en cours. Ouvre le suivi pour voir les dernières réponses.",
                      icon: "waveform", tint: Palette.sky)
        } else if run.status == "unconfirmed" || latest?.unconfirmed == true {
            RunNotice(message: "L’arrêt n’a pas été confirmé. Vérifie les effets possibles sur les fichiers avant de reprendre.")
        } else if run.status == "incomplete" || (run.unfinishedWriters ?? 0) > 0 {
            RunNotice(message: "Le journal est incomplet. Vérifie si des agents ont encore des modifications en cours avant de reprendre.")
        } else if run.status == "aborted" {
            RunNotice(message: "L’exécution a été arrêtée. Les appels déjà terminés restent disponibles.", icon: "stop.circle")
        } else if let error = receipt?.displayError {
            RunNotice(message: error, icon: "xmark.circle.fill", tint: Palette.rose)
        }
        if snapshot.incompleteTail { RunNotice(message: "Les dernières lignes du journal sont incomplètes.") }
        if let issue = studio.historyBrowser.receiptError { RunNotice(message: issue.displayMessage) }
        ForEach(Array((receipt?.displayWarnings ?? []).enumerated()), id: \.offset) { warning in
            RunNotice(message: warning.element)
        }
        permissionNotices
        if !studio.canResume(run) {
            if let path = studio.library.previousRuns?[run.id]?.path {
                RunNotice(message: AppLocalization.text("history.reopenOriginal", params: ["path": path]),
                          icon: "doc.badge.ellipsis")
            } else {
                RunNotice(message: "Les paramètres de lancement d’origine ne sont pas disponibles sur ce Mac.",
                          icon: "info.circle", tint: Palette.muted)
            }
        }
    }

    @ViewBuilder private var permissionNotices: some View {
        let warnings = receipt?.displayPermissions ?? snapshot.replayEntries.flatMap { entry in
            (entry.permissionGaps ?? []).map {
                AppLocalization.text("history.permissionEntry", params: [
                    "agent": entry.label,
                    "generation": generationName(entry.generation),
                    "message": $0.displayMessage,
                ])
            }
        }
        if !warnings.isEmpty {
            DisclosureGroup {
                ForEach(Array(warnings.enumerated()), id: \.offset) { warning in
                    RunNotice(message: warning.element)
                }
            } label: {
                Label(AppLocalization.plural("history.permissionLimits", count: warnings.count),
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Palette.amber).font(.system(size: 12, weight: .semibold))
            }
            .padding(12).background(Palette.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
            .feedbackTarget("history.permissions")
        }
    }

    private func call(_ entry: RunInspection.Entry) -> some View {
        let expanded = expandedCalls.contains(entry.id)
        let old = latest.map { entry.generation < $0.generation } == true
        let executor = Harness(rawValue: entry.executor)?.title ?? entry.executor
        let requested = entry.requestedExecutor.map {
            AppLocalization.text("run.requestedHarness", params: ["harness": Harness(rawValue: $0)?.title ?? $0])
        }
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if expanded {
                    expandedCalls.remove(entry.id)
                    lastExpanded = nil
                } else {
                    expandedCalls.insert(entry.id)
                    lastExpanded = entry.id
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold)).frame(width: 14)
                    HarnessLogo(harness: Harness(scriptID: entry.requestedExecutor ?? entry.executor) ?? .fake, size: 18)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(entry.label).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        Text([executor, requested, old ? generationName(entry.generation) : nil, entry.slot].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 11)).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 4)
                    if entry.permissionGaps?.isEmpty == false {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.amber)
                            .localizedAccessibilityLabel("Limites de permissions")
                    }
                    StatusMark(status: entry.status)
                }
                .padding(12)
            }
            .buttonStyle(StudioPlainButton(selected: expanded))
            .accessibilityValue(AppLocalization.text(expanded ? "Déplié" : "Replié"))
            .feedbackTarget("history.agent." + entry.id)
            if expanded {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array((entry.permissionGaps ?? []).enumerated()), id: \.offset) { gap in
                        RunNotice(message: gap.element.displayMessage)
                    }
                    if let value = entry.value?.formatted {
                        ResultCard(kind: .agent, subject: entry.label,
                                   value: value, target: "history.copy-agent." + entry.id,
                                   structured: entry.value?.isContainer == true)
                    }
                    if let message = entry.error?.localizedDescription {
                        RunNotice(message: message, icon: "xmark.circle", tint: Palette.rose)
                    }
                    let name = generationName(entry.generation)
                    if let usage = entry.usage {
                        Text(AppLocalization.text("history.callUsage", params: [
                            "name": name,
                            "input": AppLocalization.number(usage.input),
                            "output": AppLocalization.number(usage.output),
                        ]))
                            .font(.system(size: 12)).foregroundStyle(Palette.muted)
                            .padding(.horizontal, 14)
                    } else {
                        Text(name).font(.system(size: 12)).foregroundStyle(Palette.muted).padding(.horizontal, 14)
                    }
                }
                .padding(.bottom, 12)
            }
        }
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 10))
    }

    private func generationName(_ generation: Int) -> String {
        generation == 0 ? AppLocalization.text("history.initialExecution")
            : AppLocalization.text("history.resumeGeneration", params: ["generation": AppLocalization.number(generation)])
    }

    private var reference: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().overlay(Palette.line)
            Text([run.id, AppLocalization.date(run.date, dateStyle: .long, timeStyle: .short)].joined(separator: " · "))
                .font(.system(size: 11)).foregroundStyle(Palette.muted).textSelection(.enabled)
        }
    }
}
