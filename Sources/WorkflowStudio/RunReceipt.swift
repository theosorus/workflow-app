import Foundation

/// What the studio displayed at the end of the most recent execution.
/// dw inspect supplies the per-agent results, but the workflow's return
/// value, elapsed time and permission gaps only arrive on the live stream.
struct RunReceipt: Codable {
    let runID: String
    let executionID: String
    let status: String
    let result: String?
    let error: String?
    let warnings: [String]
    let permissions: [String]
    let durationMs: Double?
    let input: Int
    let output: Int

    init?(_ run: LiveRun) {
        guard let id = run.id, let execution = run.executionID else { return nil }
        runID = id
        executionID = execution
        status = run.status
        result = run.result
        error = run.error
        warnings = run.warnings
        permissions = run.agents.flatMap { agent in
            agent.gaps.map { message in "« \(agent.call.label) » · \(message)" }
        }
        durationMs = run.durationMs
        input = run.input
        output = run.output
    }

    private static func url(in storage: URL, runID: String) -> URL {
        storage.appendingPathComponent("Results", isDirectory: true)
            .appendingPathComponent(LocalStorage.digest(runID) + ".json")
    }

    func save(in storage: URL) async throws {
        try LocalStorage.write(self, to: Self.url(in: storage, runID: runID))
    }

    static func read(for snapshot: RunInspection, in storage: URL) async throws -> Self? {
        guard let latest = snapshot.generations.last?.executionId else { return nil }
        let file = url(in: storage, runID: snapshot.runId)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let receipt = try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
        guard receipt.runID == snapshot.runId, receipt.executionID == latest else { return nil }
        return receipt
    }
}
