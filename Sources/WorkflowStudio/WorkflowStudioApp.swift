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
                .onAppear { delegate.studio = studio }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 770)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Nouveau workflow…") { studio.createScript() }.keyboardShortcut("n")
                Button("Ouvrir un script…") { studio.openScript() }.keyboardShortcut("o")
                Divider()
                Button("Enregistrer") { studio.save() }.keyboardShortcut("s").disabled(!studio.dirty)
            }
            CommandGroup(replacing: .appSettings) {
                Button("Réglages du runtime…") { studio.settingsOpen = true }.keyboardShortcut(",")
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var studio: Studio?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let studio else { return .terminateNow }
        guard studio.allowSwitch() else { return .terminateCancel }
        guard studio.running else { return .terminateNow }
        studio.stop()
        Task {
            while studio.running { try? await Task.sleep(for: .milliseconds(100)) }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
