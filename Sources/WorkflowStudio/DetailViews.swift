import SwiftUI

struct AgentInspector: View {
    let studio: Studio
    let node: GraphNode

    @State private var prompt: String
    @State private var options: String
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
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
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
                    HStack(spacing: 5) {
                        fieldSummary("HARNAIS", agent.executor ?? "Au lancement")
                        fieldSummary("MODÈLE", agent.model ?? "Au lancement")
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        SectionCaption(text: "Prompt")
                        if let span = agent.prompt {
                            if span.text != nil {
                                editor($prompt, label: "Prompt", height: 100)
                            } else {
                                MonospaceBlock(text: span.contents(in: studio.source))
                                Text("Expression dynamique. Modifiable dans le script.")
                                    .font(.system(size: 11)).foregroundStyle(Palette.muted)
                            }
                        } else {
                            Text("Arguments calculés").font(.system(size: 11)).foregroundStyle(Palette.muted)
                        }
                    }
                    if agent.options != nil {
                        VStack(alignment: .leading, spacing: 7) {
                            SectionCaption(text: "Options JavaScript")
                            editor($options, label: "Options JavaScript de l’agent", height: 130)
                            Text("label, model, schema, dw.executor, dw.permissions")
                                .font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted)
                        }
                    }
                    Button {
                        studio.applyAgentEdits(node: node, prompt: prompt, options: options)
                    } label: {
                        Label("Appliquer au script", systemImage: "checkmark")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(StudioButton(prominent: true))
                    .disabled(studio.analyzing || (prompt == originalPrompt && options == originalOptions))
                } else if let detail = node.detail {
                    Text(detail).font(.system(size: 12)).foregroundStyle(Palette.muted)
                }
                Button {
                    studio.tab = .code
                } label: { Label("Voir le script", systemImage: "chevron.left.forwardslash.chevron.right") }
                    .buttonStyle(StudioButton())
            }
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: .infinity)
    }

    private func fieldSummary(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionCaption(text: label)
            Text(value).font(.system(size: 11, weight: .medium)).lineLimit(1).help(value)
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 6))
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

    var body: some View {
        if let run {
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(run.workflow).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        Text([run.harness.title, run.id].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.muted)
                    }
                    Spacer()
                    StatusMark(status: run.status)
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(usage(run)).font(.system(size: 11, design: .monospaced)).monospacedDigit()
                            .foregroundStyle(run.budget.map { run.output >= $0 } == true ? Palette.amber : Palette.ink)
                        if let cap = run.budget {
                            ProgressView(value: min(1, Double(run.output) / Double(cap)))
                                .tint(Palette.mint).frame(width: 105)
                        }
                    }
                }
                .padding(15).background(Palette.sidebar)
                Divider().overlay(Palette.line)
                HStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            if run.agents.isEmpty, let phase = run.phase { SectionCaption(text: phase) }
                            ForEach(Array(run.agents.enumerated()), id: \.element.id) { index, agent in
                                if let phase = agent.call.phase, index == 0 || run.agents[index - 1].call.phase != phase {
                                    SectionCaption(text: phase).padding(.top, 4)
                                }
                                Button { selection = agent.id } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(agent.call.label).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                        HStack {
                                            StatusMark(status: agent.status)
                                            if !agent.gaps.isEmpty { Image(systemName: "exclamationmark.triangle").foregroundStyle(Palette.amber) }
                                        }
                                    }
                                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(selection == agent.id ? Palette.card : Palette.panel, in: RoundedRectangle(cornerRadius: 6))
                                }
                                .buttonStyle(.plain)
                            }
                            Button { selection = nil } label: { Label("Bilan du run", systemImage: "list.bullet.rectangle") }
                                .buttonStyle(StudioButton()).padding(.top, 7)
                        }.padding(12)
                    }
                    .frame(width: 195)
                    Divider().overlay(Palette.line)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            if let agent = run.agents.first(where: { $0.id == selection }) {
                                agentDetails(agent)
                            } else {
                                SectionCaption(text: "Résultat")
                                if let result = run.result { MonospaceBlock(text: result) }
                                if let error = run.error { Text(error).foregroundStyle(Palette.rose).textSelection(.enabled) }
                                ForEach(Array(run.warnings.enumerated()), id: \.offset) { warning in
                                    Text(warning.element).foregroundStyle(Palette.amber)
                                }
                                let gapCount = run.agents.reduce(0) { $0 + $1.gaps.count }
                                if gapCount > 0 {
                                    Label("Permissions non appliquées (\(gapCount)). Consulte les agents signalés.", systemImage: "exclamationmark.triangle")
                                        .foregroundStyle(Palette.amber).font(.system(size: 12))
                                }
                                if !run.diagnostics.isEmpty { MonospaceBlock(text: run.diagnostics) }
                                if run.result == nil && run.error == nil {
                                    Text(run.status == "running" ? "Le résultat apparaîtra à la fin du run." : "Aucun résultat renvoyé.")
                                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                                }
                                if !run.logs.isEmpty {
                                    SectionCaption(text: "Journal du script")
                                    MonospaceBlock(text: run.logs.joined(separator: "\n"))
                                }
                            }
                        }
                        .padding(15).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        } else {
            EmptyPanel(icon: "waveform", title: "Aucune exécution en cours",
                       message: "Lance le workflow pour suivre les agents et les jetons de sortie.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func usage(_ run: LiveRun) -> String {
        if let cap = run.budget { return "\(run.output) / \(cap) jetons de sortie" }
        return "\(run.output) jetons de sortie"
    }

    private func agentDetails(_ agent: LiveAgent) -> some View {
        Group {
            Text(agent.call.label).font(.system(size: 16, weight: .semibold))
            Text([agent.call.phase, agent.call.slot, agent.call.executor, agent.call.model,
                  "\(agent.output) jetons de sortie"].compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.muted)
            ForEach(Array(agent.gaps.enumerated()), id: \.offset) { gap in
                Label(gap.element, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12)).foregroundStyle(Palette.amber)
                    .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    .textSelection(.enabled)
            }
            SectionCaption(text: "Flux de l’agent")
            if agent.activity.isEmpty {
                Text("Aucun événement d’activité pour cet appel.").font(.system(size: 12)).foregroundStyle(Palette.muted)
            }
            ForEach(Array(agent.activity.enumerated()), id: \.offset) { item in
                MonospaceBlock(text: item.element)
            }
        }
    }
}

struct RuntimeSheet: View {
    let studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var settings: RuntimeSettings

    init(studio: Studio) {
        self.studio = studio
        _settings = State(initialValue: studio.library.settings)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Runtime local").font(.title2.weight(.semibold))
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
            Text("L’app utilise les sessions et fournisseurs configurés dans les harnais locaux.")
                .font(.system(size: 11)).foregroundStyle(Palette.muted)
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Enregistrer") {
                    studio.configure(settings)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 485)
    }

    private func pickFile() -> String? {
        let panel = NSOpenPanel()
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}

struct LaunchSheet: View {
    let studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var options: LaunchOptions
    @State private var error: String?

    init(studio: Studio, directory: String) {
        self.studio = studio
        _options = State(initialValue: LaunchOptions(directory: directory))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Lancer le workflow").font(.title2.weight(.semibold))
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    Picker("Harnais par défaut", selection: $options.harness) {
                        ForEach(Harness.allCases) { harness in Text(harness.title).tag(harness) }
                    }
                    if options.harness != .fake {
                        ForEach(Harness.allCases.filter { $0 != .fake }) { harness in
                            if harness != options.harness {
                                Toggle("Autoriser \(harness.title)", isOn: Binding(
                                    get: { options.additionalHarnesses.contains(harness) },
                                    set: { enabled in
                                        if enabled { options.additionalHarnesses.insert(harness) }
                                        else { options.additionalHarnesses.remove(harness) }
                                    }
                                ))
                            }
                            if harness == options.harness || options.additionalHarnesses.contains(harness) {
                                TextField("Modèles autorisés pour \(harness.title)", text: Binding(
                                    get: { options.models[harness] ?? "" },
                                    set: { options.models[harness] = $0 }
                                ))
                                .accessibilityLabel("Modèles de \(harness.title)")
                            }
                        }
                        Text("Sépare les identifiants par des virgules. Le premier modèle est utilisé par défaut.")
                            .font(.system(size: 11)).foregroundStyle(Palette.muted)
                    }
                    SectionCaption(text: "Dossier de travail")
                    HStack {
                        TextField("Dossier", text: $options.directory)
                        Button("Choisir…") {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            if panel.runModal() == .OK, let url = panel.url { options.directory = url.path }
                        }
                    }
                    SectionCaption(text: "Arguments JSON")
                    TextEditor(text: $options.args)
                        .font(.system(size: 12, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(6).frame(height: 80)
                        .background(Palette.background, in: RoundedRectangle(cornerRadius: 6))
                        .accessibilityLabel("Arguments JSON")
                    HStack(spacing: 10) {
                        TextField("Budget (jetons de sortie)", text: $options.budget)
                        TextField("Agents simultanés", text: $options.concurrency)
                    }
                    if let error { Text(error).foregroundStyle(Palette.amber).font(.system(size: 12)) }
                }
                .padding(2)
            }
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(options.harness == .fake ? "Simuler" : "Lancer") {
                    do { try studio.launch(options) }
                    catch { self.error = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22).frame(width: 505)
        .frame(height: options.harness == .fake ? 385 : 505)
    }
}
