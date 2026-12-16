import SwiftUI

@main
@MainActor
struct WorkflowStudioApp: App {
    @State private var studio = Studio()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Dynamic Workflow", id: "workspace") {
            StudioView(studio: studio)
                .frame(minWidth: 940, minHeight: 570)
                .modifier(IncomingScripts(studio: studio))
                .onAppear { delegate.studio = studio }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 770)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Nouveau workflow avec le Builder") { studio.newBuilder() }.keyboardShortcut("n").disabled(studio.builder.busy)
                Button("Écrire un script…") { studio.createScript() }.keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Ouvrir un script…") { studio.openScript() }.keyboardShortcut("o")
                Button("Ouvrir le Builder") { studio.showBuilder() }.keyboardShortcut("b", modifiers: [.command, .shift])
                Divider()
                Button("Enregistrer") { studio.save() }.keyboardShortcut("s").disabled(!studio.dirty || studio.fileIssue != nil)
                Button("Enregistrer une copie…") { studio.saveCopy() }.keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(studio.area != .workflow || studio.selectedFile == nil)
            }
            CommandGroup(replacing: .appSettings) {
                Button("Connexions…") { studio.showConnections() }.keyboardShortcut(",")
            }
            CommandMenu("Workflow") {
                Button("Rechercher…") { studio.searchOpen = true }.keyboardShortcut("k")
                Button("Bibliothèque") { studio.showLibrary() }.keyboardShortcut("l", modifiers: [.command, .shift])
                Button("Historique") { studio.loadHistory() }.keyboardShortcut("h", modifiers: [.command, .shift])
                Divider()
                Group {
                    Button("Graphe") { studio.showTab(.graph) }.keyboardShortcut("1")
                    Button("Script") { studio.showTab(.code) }.keyboardShortcut("2")
                    Button("Activité") { studio.showTab(.run) }.keyboardShortcut("3")
                    Button("Réglages du workflow") { studio.showWorkflowSettings() }
                    Button("Modifier avec le Builder") { studio.showBuilder(usingCurrentScript: true) }
                        .disabled(studio.builder.busy)
                    Button("Préparer le lancement…") { studio.prepareLaunch() }
                        .keyboardShortcut("r").disabled(!studio.canLaunch)
                }
                .disabled(studio.area != .workflow)
                if studio.running {
                    Divider()
                    Button("Afficher l’exécution en cours") { studio.showActiveRun() }
                    Button("Arrêter l’exécution") { studio.stop() }.disabled(studio.stopping)
                }
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var studio: Studio?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let studio else { return .terminateNow }
        studio.builder.flushInput()
        guard studio.allowSwitch() else { return .terminateCancel }
        guard studio.running || studio.builder.busy else { return .terminateNow }
        studio.stop()
        studio.builder.stop()
        Task {
            while studio.running || studio.builder.busy { try? await Task.sleep(for: .milliseconds(100)) }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
