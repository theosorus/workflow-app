import AppKit
import SwiftUI

struct StatusMark: View {
    let status: String

    private var style: (String, Color) {
        switch status {
        case "running": ("En cours", Palette.violet)
        case "completed", "ok": ("Terminé", Palette.mint)
        case "cached": ("Réutilisé", Palette.mint)
        case "aborted": ("Arrêté", Palette.amber)
        case "skipped": ("Ignoré", Palette.muted)
        case "partial": ("Résultat partiel", Palette.amber)
        case "incomplete", "unfinished": ("Incomplet", Palette.amber)
        case "unconfirmed": ("Arrêt non confirmé", Palette.amber)
        default: ("Échec", Palette.rose)
        }
    }

    var body: some View {
        Label {
            Text(style.0).lineLimit(1)
        } icon: {
            Circle().fill(style.1).frame(width: 6, height: 6)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(style.1)
    }
}

struct RunView: View {
    let run: LiveRun?
    @Binding var selection: String?

    private enum ScrollAnchor: Hashable { case latest }

    var body: some View {
        if let run {
            VStack(spacing: 0) {
                runHeader(run)
                Divider().overlay(Palette.line)
                HStack(spacing: 0) {
                    navigation(run)
                    Divider().overlay(Palette.line)
                    runContent(run)
                }
            }
        } else {
            EmptyPanel(icon: "waveform", title: "Aucune exécution pour ce workflow",
                       message: "Lance le workflow pour suivre les agents et retrouver son résultat.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func runHeader(_ run: LiveRun) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Text(run.harness.title).font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                    StatusMark(status: run.status)
                }
                if let subtitle = headerDetail(run) {
                    Text(subtitle)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }
            Spacer(minLength: 10)
            usage(run)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 11)
        .background(Palette.panel)
    }

    private func headerDetail(_ run: LiveRun) -> String? {
        let pieces = [run.status == "running" ? run.phase : nil, run.id].compactMap { $0 }
        return pieces.isEmpty ? nil : pieces.joined(separator: " · ")
    }

    private func usage(_ run: LiveRun) -> some View {
        let reachedBudget = run.budget.map { run.output >= $0 } ?? false
        return VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 7) {
                Text("Jetons de sortie").font(.system(size: 11)).foregroundStyle(Palette.muted)
                Text(run.budget.map { "\(run.output.formatted()) / \($0.formatted())" } ?? run.output.formatted())
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(reachedBudget ? Palette.amber : Palette.ink)
            }
            if let cap = run.budget, cap > 0 {
                ProgressView(value: min(1, Double(run.output) / Double(cap)))
                    .tint(reachedBudget ? Palette.amber : Palette.mint)
                    .frame(width: 118)
                    .accessibilityLabel("Budget de jetons de sortie")
                    .accessibilityValue("\(run.output.formatted()) sur \(cap.formatted())")
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func navigation(_ run: LiveRun) -> some View {
        let active = run.agents.filter { $0.status == "running" }.count
        let repeatedNames = Dictionary(grouping: run.agents, by: \.call.label).filter { $0.value.count > 1 }
        return VStack(alignment: .leading, spacing: 0) {
            Button { selection = nil } label: {
                HStack(spacing: 8) {
                    Image(systemName: "list.bullet.rectangle")
                        .foregroundStyle(selection == nil ? Palette.mint : Palette.muted)
                    Text("Bilan").font(.system(size: 12, weight: .semibold))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(selection == nil ? Palette.card : Palette.panel, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selection == nil ? .isSelected : [])
            .feedbackTarget("run.summary")
            .padding(.horizontal, 9).padding(.vertical, 6)

            HStack(spacing: 7) {
                SectionCaption(text: "Agents")
                Text(run.agents.count.formatted()).font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Palette.muted)
                Spacer(minLength: 0)
                if active > 0 {
                    Text("\(active) \(active == 1 ? "actif" : "actifs")")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.violet)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 5)
            Divider().overlay(Palette.line)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(run.agents.enumerated()), id: \.element.id) { index, agent in
                        if let phase = agent.call.phase, index == 0 || run.agents[index - 1].call.phase != phase {
                            SectionCaption(text: phase).padding(.horizontal, 2).padding(.top, 4)
                        }
                        agentButton(agent, showSlot: repeatedNames[agent.call.label] != nil)
                    }
                    if run.agents.isEmpty {
                        Text(run.status == "running" ? "En attente du premier agent." : "Aucun appel agent.")
                            .font(.system(size: 11)).foregroundStyle(Palette.muted).padding(3)
                    }
                }
                .padding(.horizontal, 9).padding(.vertical, 5)
            }
        }
        .frame(width: 195)
        .background(Palette.sidebar)
    }

    private func agentButton(_ agent: LiveAgent, showSlot: Bool) -> some View {
        let selected = selection == agent.id
        return Button { selection = agent.id } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(agent.call.label).font(.system(size: 12, weight: .semibold)).lineLimit(2)
                HStack(spacing: 6) {
                    StatusMark(status: agent.status)
                    if !agent.gaps.isEmpty {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 10))
                            .foregroundStyle(Palette.amber)
                            .accessibilityLabel("Écart de permissions")
                    }
                    if showSlot {
                        Spacer(minLength: 1)
                        Text(agent.call.slot)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1).truncationMode(.head)
                    }
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Palette.card : Palette.panel, in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.mint.opacity(0.5), lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .feedbackTarget("run.agent.\(agent.id)")
    }

    private func runContent(_ run: LiveRun) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if let agent = run.agents.first(where: { $0.id == selection }) {
                        agentDetails(agent) {
                            proxy.scrollTo(ScrollAnchor.latest, anchor: .bottom)
                        }
                    } else {
                        summary(run)
                    }
                }
                .padding(15).frame(maxWidth: .infinity, alignment: .leading)
            }
            // Each selection has its own content and starts at its heading.
            .id(selection)
        }
    }

    @ViewBuilder
    private func summary(_ run: LiveRun) -> some View {
        if let error = run.error {
            notice(error, icon: "xmark.circle", tint: Palette.rose)
        }

        if let result = run.result {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Résultat").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(result, forType: .string)
                    } label: {
                        Label("Copier", systemImage: "document.on.document")
                    }
                    .buttonStyle(StudioButton())
                    .accessibilityLabel("Copier le résultat")
                    .feedbackTarget("run.copy-result")
                }
                Text(result)
                    .textSelection(.enabled)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Palette.background, in: RoundedRectangle(cornerRadius: 6))
            }
            .padding(12).background(Palette.panel, in: RoundedRectangle(cornerRadius: 9))
        } else if run.error == nil && run.status == "running" {
            HStack(spacing: 9) {
                ProgressView().controlSize(.small)
                Text("En attente du résultat").font(.system(size: 13, weight: .medium))
            }
        } else if run.error == nil {
            Text(run.status == "aborted" ? "Exécution arrêtée avant le résultat." : "Aucune valeur retournée.")
                .font(.system(size: 13)).foregroundStyle(Palette.muted)
        }

        ForEach(Array(run.warnings.enumerated()), id: \.offset) { warning in
            notice(warning.element, icon: "exclamationmark.triangle", tint: Palette.amber)
        }

        if let agentWithGap = run.agents.first(where: { !$0.gaps.isEmpty }) {
            let gapCount = run.agents.reduce(0) { $0 + $1.gaps.count }
            VStack(alignment: .leading, spacing: 8) {
                notice("\(gapCount) \(gapCount == 1 ? "écart de permissions" : "écarts de permissions")",
                       icon: "exclamationmark.triangle", tint: Palette.amber)
                Button("Voir les permissions de l’agent") { selection = agentWithGap.id }
                    .buttonStyle(StudioButton())
            }
        }

        if !run.logs.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Text("Journal du script").font(.system(size: 13, weight: .semibold))
                MonospaceBlock(text: run.logs.joined(separator: "\n"))
            }
        }
        if !run.diagnostics.isEmpty {
            DisclosureGroup("Diagnostics du runtime") {
                MonospaceBlock(text: run.diagnostics).padding(.top, 7)
            }
            .font(.system(size: 12, weight: .medium))
        }
    }

    @ViewBuilder
    private func agentDetails(_ agent: LiveAgent, latest: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(agent.call.label).font(.system(size: 16, weight: .semibold))
                Spacer(minLength: 10)
                StatusMark(status: agent.status).fixedSize()
            }
            Text(executionDetails(agent.call))
                .font(.system(size: 12)).foregroundStyle(Palette.muted)
                .textSelection(.enabled)
            HStack {
                Text(agent.call.slot).foregroundStyle(Palette.muted)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Text("\(agent.output.formatted()) jetons de sortie").monospacedDigit()
            }
            .font(.system(size: 11, design: .monospaced))
            .textSelection(.enabled)
        }
        .padding(12).background(Palette.panel, in: RoundedRectangle(cornerRadius: 9))

        ForEach(Array(agent.gaps.enumerated()), id: \.offset) { gap in
            notice(gap.element, icon: "exclamationmark.triangle", tint: Palette.amber)
        }

        HStack {
            Text("Activité de l’agent").font(.system(size: 13, weight: .semibold))
            Spacer()
            if agent.activity.count > 3 {
                Button(action: latest) {
                    Label("Derniers événements", systemImage: "arrow.down")
                }
                .buttonStyle(StudioButton())
            }
        }
        if agent.activity.isEmpty {
            Text(agent.status == "running" ? "En attente du premier événement." : "Aucun événement enregistré pour cet appel.")
                .font(.system(size: 12)).foregroundStyle(Palette.muted)
        }
        ForEach(Array(agent.activity.enumerated()), id: \.offset) { item in
            MonospaceBlock(text: item.element)
        }
        Color.clear.frame(height: 1).accessibilityHidden(true).id(ScrollAnchor.latest)
    }

    private func executionDetails(_ call: AgentCall) -> String {
        let executor = Harness(rawValue: call.executor)?.title ?? call.executor
        let requested = call.requestedExecutor.map { "\(Harness(rawValue: $0)?.title ?? $0) demandé" }
        return [call.phase, executor, requested, call.model].compactMap { $0 }.joined(separator: " · ")
    }

    private func notice(_ message: String, icon: String, tint: Color) -> some View {
        Label(message, systemImage: icon)
            .font(.system(size: 12))
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
            .textSelection(.enabled)
    }
}

struct RuntimeSheet: View {
    let studio: Studio
    let initialHarness: Harness
    @Environment(\.dismiss) private var dismiss
    @State private var settings: RuntimeSettings
    @State private var profiles: HarnessProfiles
    @State private var tab = 0
    @State private var error: String?

    init(studio: Studio, initialHarness: Harness = .claude) {
        self.studio = studio
        self.initialHarness = initialHarness
        _settings = State(initialValue: studio.library.settings)
        _profiles = State(initialValue: studio.profiles)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Connexions").font(.title2.weight(.semibold))
            Picker("Réglages", selection: $tab) {
                Text("Fournisseurs et ressources").tag(0)
                Text("Runtime local").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if tab == 0 {
                ProfileSettingsView(profiles: $profiles, initialHarness: initialHarness)
            } else {
                runtimePaths
            }
            if let error { Text(error).foregroundStyle(Palette.amber).font(.system(size: 12)).textSelection(.enabled) }
            Divider().overlay(Palette.line)
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Enregistrer") {
                    do {
                        try profiles.save(to: studio.storage)
                        studio.profiles = profiles
                        studio.configure(settings)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 760, height: 620)
    }

    private var runtimePaths: some View {
        VStack(alignment: .leading, spacing: 12) {
            let location = RuntimeClient(settings: settings).location
            Text(location?.path ?? "Runtime introuvable")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(location == nil ? Palette.amber : Palette.mint)
                .textSelection(.enabled)
            SectionCaption(text: "Exécutable dw")
            HStack {
                TextField("Détection automatique", text: $settings.cli)
                Button("Choisir…") { if let path = pickFile() { settings.cli = path } }
            }
            SectionCaption(text: "Exécutable Node.js")
            HStack {
                TextField("Détection automatique", text: $settings.node)
                Button("Choisir…") { if let path = pickFile() { settings.node = path } }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func pickFile() -> String? {
        let panel = NSOpenPanel()
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}
