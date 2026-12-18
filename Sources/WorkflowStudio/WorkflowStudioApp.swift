import SwiftUI

@main
@MainActor
struct WorkflowStudioApp: App {
    @State private var studio = Studio()
    @State private var titleBarInset: CGFloat = 0
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Dynamic Workflow", id: "workspace") {
            StudioView(studio: studio)
                // AppKit adds the title bar's safe area to the minimum frame.
                // Studio already leaves room for the three window controls.
                .frame(minWidth: 940, minHeight: max(0, 570 - titleBarInset))
                .ignoresSafeArea(.container, edges: .top)
                .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { titleBarInset = $0 }
                .modifier(IncomingScripts(studio: studio))
                .onAppear { delegate.studio = studio }
                .background { TallTitleBar().accessibilityHidden(true) }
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
                Button("Tableau") { studio.showLibrary() }.keyboardShortcut("l", modifiers: [.command, .shift])
                Button("Historique") { studio.loadHistory() }.keyboardShortcut("h", modifiers: [.command, .shift])
                Divider()
                Group {
                    ForEach(Studio.Tab.allCases, id: \.self) { tab in
                        Button(tab.rawValue) { studio.showTab(tab) }.keyboardShortcut(tab.shortcut)
                    }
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

/// Center the window controls on the height of the studio's own title bar.
/// An empty unified toolbar would do it too, but it swallows the clicks meant
/// for the buttons below it. AppKit resets the positions on every layout.
private struct TallTitleBar: NSViewRepresentable {
    static let height: CGFloat = 52

    final class Probe: NSView {
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            let changes = [NSWindow.didResizeNotification, NSWindow.didExitFullScreenNotification, NSWindow.didBecomeKeyNotification,
                           NSWindow.didResignKeyNotification, NSWindow.didEndSheetNotification]
            observers = changes.map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.align() }
                }
            }
            DispatchQueue.main.async { [weak self] in self?.align() }
        }

        override func layout() {
            super.layout()
            align()
        }

        private func align() {
            guard let window, !window.styleMask.contains(.fullScreen),
                  let close = window.standardWindowButton(.closeButton), let bar = close.superview, let container = bar.superview else { return }
            let height = TallTitleBar.height
            container.frame = NSRect(x: container.frame.minX, y: window.frame.height - height, width: container.frame.width, height: height)
            bar.frame = container.bounds
            var x: CGFloat = 18
            for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                guard let button = window.standardWindowButton(kind) else { continue }
                button.setFrameOrigin(NSPoint(x: x, y: ((height - button.frame.height) / 2).rounded()))
                x += 21
            }
        }
    }

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) { view.needsLayout = true }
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
