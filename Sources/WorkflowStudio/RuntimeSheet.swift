import AppKit
import SwiftUI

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
