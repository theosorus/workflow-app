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
                Button("Nouveau workflow avec le Builder") { studio.newBuilder() }.keyboardShortcut("n")
                Button("Nouveau script vide…") { studio.createScript() }.keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Ouvrir un script…") { studio.openScript() }.keyboardShortcut("o")
                Button("Ouvrir le builder") { studio.showBuilder() }.keyboardShortcut("b", modifiers: [.command, .shift])
                Divider()
                Button("Enregistrer") { studio.save() }.keyboardShortcut("s").disabled(!studio.dirty)
            }
            CommandGroup(replacing: .appSettings) {
                Button("Connexions…") { studio.settingsOpen = true }.keyboardShortcut(",")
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
