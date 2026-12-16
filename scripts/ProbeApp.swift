import AppKit
import Foundation

/// Exercise the packaged app through Launch Services, without targeting
/// another running copy or the user's library. The shell wrapper assigns
/// a unique bundle ID and signs a disposable copy.
@main
@MainActor
struct ProbeApp {
    struct Library: Decodable {
        struct File: Decodable { let path: String; let title: String }
        let selected: String?
        let files: [File]
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static func main() async {
        do {
            try await check()
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    static func check() async throws {
        guard CommandLine.arguments.count == 4 else { throw Failure("Utilise scripts/probe-app.sh.") }
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true).resolvingSymlinksInPath()
        let app = root.appendingPathComponent("Dynamic Workflow.app", isDirectory: true)
        let id = CommandLine.arguments[2]
        guard id.hasPrefix("local.dynamic-workflow.probe-"), Bundle(url: app)?.bundleIdentifier == id else {
            throw Failure("La copie de test n’est pas isolée.")
        }
        let storage = root.appendingPathComponent("Test Library", isDirectory: true)
        let archive = storage.appendingPathComponent("Library.json")
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.allowsRunningApplicationSubstitution = false
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.promptsUserIfNeeded = false
        configuration.hides = true
        configuration.environment = ["WORKFLOW_STUDIO_HOME": storage.path, "WORKFLOW_DW": CommandLine.arguments[3],
                                     "PATH": ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"]
        let scripts = [("Essai d’ouverture 🌿", "test workflow.js"), ("Deuxième fichier", "édition.mjs")]
        var process: NSRunningApplication?
        func stop() async {
            guard let process, !process.isTerminated else { return }
            process.terminate()
            for _ in 0..<60 {
                if process.isTerminated { return }
                try? await Task.sleep(for: .milliseconds(50))
            }
            if !process.isTerminated { process.forceTerminate() }
        }
        do {
            for (index, pair) in scripts.enumerated() {
                let file = root.appendingPathComponent(pair.1)
                let script = """
                export const meta = { name: "\(pair.0)", description: "Test du Finder" };
                throw new Error("Ce script ne doit pas être lancé.");
                """
                try Data(script.utf8).write(to: file, options: .withoutOverwriting)
                let candidate = try await NSWorkspace.shared.open([file], withApplicationAt: app, configuration: configuration)
                guard candidate.bundleIdentifier == id, candidate.bundleURL?.resolvingSymlinksInPath().path == app.path else {
                    throw Failure("Le processus lancé ne correspond pas à la copie isolée.")
                }
                if let process, process.processIdentifier != candidate.processIdentifier {
                    candidate.terminate()
                    throw Failure("Une seconde instance a été lancée.")
                }
                process = candidate
                configuration.createsNewApplicationInstance = false
                let clock = SuspendingClock()
                let deadline = clock.now.advanced(by: .seconds(15))
                var observed: Library?
                while clock.now < deadline && !candidate.isTerminated {
                    if let data = try? Data(contentsOf: archive), let library = try? JSONDecoder().decode(Library.self, from: data) {
                        observed = library
                        if library.selected == file.path && library.files.contains(where: { $0.path == file.path && $0.title == pair.0 }) { break }
                    }
                    try await Task.sleep(for: .milliseconds(100))
                }
                guard let observed, observed.selected == file.path, observed.files.count == index + 2,
                      observed.files.contains(where: { $0.path == file.path && $0.title == pair.0 }),
                      FileManager.default.fileExists(atPath: storage.appendingPathComponent("prise-en-main.js").path),
                      try String(contentsOf: file, encoding: .utf8) == script else {
                    throw Failure("Ouverture non confirmée pour \(pair.1). Sélection · \(observed?.selected ?? "aucune").")
                }
                print("\(index == 0 ? "Démarrage" : "Instance ouverte") · \(pair.0) · \(observed.files.count) fichiers")
            }
            let runs = storage.appendingPathComponent("Runs")
            if let entries = try? FileManager.default.contentsOfDirectory(atPath: runs.path), !entries.isEmpty {
                throw Failure("Un fichier a été exécuté lors de l’ouverture.")
            }
        } catch {
            await stop()
            throw error
        }
        await stop()
    }
}
