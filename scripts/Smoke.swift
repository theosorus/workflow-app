import Foundation

@main
@MainActor
struct Smoke {
    static func main() async {
        do {
            let runtime = URL(fileURLWithPath: CommandLine.arguments[1])
            try await checkStreaming()
            try checkUTF16()
            try await checkWorkflow(runtime)
            print("Flux NDJSON, édition du script, simulation et historique vérifiés.")
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    private static func checkStreaming() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/cat")
        let input = Pipe()
        process.standardInput = input
        let job = try RuntimeJob(process: process)
        defer { try? input.fileHandleForWriting.close() }
        var line: String?
        var status: Int32?
        let capture = Task {
            for await record in job.records {
                switch record {
                case let .line(bytes): line = String(decoding: bytes, as: UTF8.self)
                case let .exit(code): status = code
                default: break
                }
            }
        }
        try input.fileHandleForWriting.write(contentsOf: Data("déjà reçu\n".utf8))
        try await wait("lecture avant la fin du processus") { line != nil }
        try check(line == "déjà reçu", "La ligne UTF-8 du flux est incorrecte.")
        try input.fileHandleForWriting.close()
        await capture.value
        try check(status == 0, "Le processus de test a échoué.")
    }

    private static func checkUTF16() throws {
        let span = SourceSpan(start: 9, end: 12, text: "é", insert: nil)
        try check(span.contents(in: "🌿 agent(\"é\")") == "\"é\"", "La plage JavaScript UTF-16 est incorrecte.")
    }

    private static func checkWorkflow(_ cli: URL) async throws {
        let storage = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: storage) }
        let studio = Studio(storage: storage)
        studio.configure(RuntimeSettings(cli: cli.path, node: ""))

        try await wait("analyse du script") { !studio.analyzing }
        guard let graph = studio.graph else { throw StudioError(studio.graphError ?? "Graphe absent.") }
        try check(graph.nodes.map(\.kind) == [.phase, .parallel, .phase, .agent, .loop], "Structure du graphe inattendue.")
        guard let agent = graph.flattened.first(where: { $0.kind == .agent }),
              let span = agent.agent?.options else { throw StudioError("Options de l’agent absentes.") }

        let edited = "Révise le README avec attention 🌿."
        studio.applyAgentEdits(node: agent, prompt: edited, options: span.contents(in: studio.source))
        try await wait("analyse après modification") { !studio.analyzing }
        try check(studio.dirty, "L’édition de l’agent n’a pas changé le script.")
        try check(studio.graph?.flattened.first { $0.id == agent.id }?.agent?.prompt?.text == edited,
                  "L’édition n’est pas reflétée dans le graphe.")

        var options = LaunchOptions(directory: storage.path)
        options.args = "{\"relectures\":2,\"sujet\":\"Onboarding\"}"
        options.budget = "50"
        try studio.launch(options)
        try await wait("fin de la simulation") { !studio.running }
        try check(!studio.dirty, "Le script est resté modifié après le lancement.")
        try check(studio.liveRun?.status == "completed", studio.liveRun?.error ?? "La simulation a échoué.")
        try check(studio.liveRun?.agents.count == 5, "Le nombre d’agents exécutés est incorrect.")
        try check(studio.liveRun?.budget == 50, "Le budget configuré est absent.")
        try check(studio.liveRun?.result?.contains("Onboarding") == true, "Les arguments ne sont pas arrivés au script.")
        guard let file = studio.selectedFile else { throw StudioError("Script absent de la bibliothèque.") }
        let saved = try String(contentsOf: file.url, encoding: .utf8)
        try check(saved.contains(edited), "Le script enregistré est incorrect.")

        studio.loadHistory()
        try await wait("chargement de l’historique") { !studio.loadingHistory }
        guard let entry = studio.history.first else { throw StudioError(studio.historyError ?? "Run absent de l’historique.") }
        try check(entry.runId == studio.liveRun?.id, "Le run journalisé diffère de la simulation.")
        studio.inspect(entry)
        try await wait("lecture du journal") { studio.inspection != nil || studio.historyError != nil }
        try check(studio.inspection?.replayEntries.count == 5, studio.historyError ?? "Le journal est incomplet.")
    }

    private static func check(_ value: Bool, _ message: String) throws {
        if !value { throw StudioError(message) }
    }

    private static func wait(_ step: String, until condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let end = clock.now.advanced(by: .seconds(6))
        while !condition() && clock.now < end { try await Task.sleep(for: .milliseconds(20)) }
        if !condition() { throw StudioError("Délai dépassé pour \(step).") }
    }
}
